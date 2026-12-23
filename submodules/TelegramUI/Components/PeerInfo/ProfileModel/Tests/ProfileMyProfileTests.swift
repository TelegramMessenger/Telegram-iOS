import XCTest
@testable import ProfileModel

/// My Profile at rest (slice 7b, O §2–§5): the user layout with its own menus, no contact rows, no buttons.
final class ProfileMyProfileTests: XCTestCase {
    private func kinds(_ entries: [ProfileMenuEntry]) -> [String] {
        return entries.map { entry in
            switch entry {
            case .separator:
                return "-"
            case let .item(item):
                return "\(item.kind)\(item.isDestructive ? "!" : "")"
            }
        }
    }

    private var context: ProfileRowContext {
        return ProfileRowContext(accountIsFromUS: false, birthdayGiftAllowed: true, canTranslateBio: false, isMyProfile: true)
    }

    private func snapshot() -> ProfileSnapshot {
        var s = ProfileSnapshot(
            title: "Me",
            statusText: "online",
            level: nil,
            badge: nil,
            look: .standard,
            buttons: [],
            isContact: false,
            isSupport: false,
            isDeleted: false,
            isBot: false,
            isFake: false,
            isScam: false,
            isBlocked: false,
            phone: "+1 555 0100",
            usernames: ProfileUsernames(main: "me", additional: []),
            birthday: nil,
            about: "Bio",
            note: nil,
            headerHasMore: false,
            canReport: true,
            hasEncryptionKey: false
        )
        s.isMyProfile = true
        return s
    }

    /// No Add to Contacts, Block, Report or the encryption key (today's are under `!isMyProfile`, PIT:446).
    func test_myProfile_noContactRows() {
        let content = profileContent(self.snapshot())
        XCTAssertEqual(content.actionRows, [])
        XCTAssertEqual(content.infoRows.count, 3)
    }

    /// Phone: Edit (the change-number flow) and Copy; no call items (OPH:87-145). The tap opens the menu; +888 its
    /// collectible info.
    func test_myProfile_phoneMenu() {
        let interaction = profileRowInteraction(.phone("+1 555 0100", isAnonymous: false), context: self.context)
        XCTAssertEqual(self.kinds(interaction.menu), ["editPhone", "copyPhone"])
        XCTAssertEqual(interaction.tap, .menu)
        XCTAssertEqual(profileRowInteraction(.phone("+888 1", isAnonymous: true), context: self.context).tap, .perform(.openPhoneCollectible))
    }

    /// Username: Edit and Copy; the tap shares (OUN:12-55).
    func test_myProfile_usernameMenu() {
        let interaction = profileRowInteraction(.username(main: "me", additional: []), context: self.context)
        XCTAssertEqual(self.kinds(interaction.menu), ["editUsername", "copyUsername"])
        XCTAssertEqual(interaction.tap, .perform(.shareUsername))
    }

    /// Birthday and Bio: the tap opens the menu, Edit first (OBD:13-67, OBI:17-138); today's birthday gift icon stays.
    func test_myProfile_birthdayAndBioMenus() {
        let birthday = profileRowInteraction(.birthday("1 Jan", isToday: true), context: self.context)
        XCTAssertEqual(self.kinds(birthday.menu), ["editBirthday", "copyBirthday"])
        XCTAssertEqual(birthday.tap, .menu)
        XCTAssertEqual(birthday.iconAction, .sendGift)
        let bio = profileRowInteraction(.bio("Bio"), context: self.context)
        XCTAssertEqual(self.kinds(bio.menu), ["editBio", "copyBio"])
        XCTAssertEqual(bio.tap, .menu)
        XCTAssertEqual(self.kinds(profileRowInteraction(.bio("Bio"), context: ProfileRowContext(accountIsFromUS: false, birthdayGiftAllowed: true, canTranslateBio: true, isMyProfile: true)).menu), ["editBio", "copyBio", "translateBio"])
    }

    /// Business hours: Edit, Copy, Remove (a destructive item whose submenu confirms); location: Open, Copy, Edit, Remove
    /// (BIZ:40-83, :120-173).
    func test_myProfile_businessMenus() {
        let hours = profileRowInteraction(.businessHours, context: self.context)
        XCTAssertEqual(self.kinds(hours.menu), ["editBusinessHours", "copyBusinessHours", "removeBusinessHours!"])
        guard case let .item(remove) = hours.menu[2] else {
            return XCTFail("no Remove")
        }
        XCTAssertEqual(self.kinds(remove.submenu ?? []), ["removeBusinessHoursTitle", "confirmRemoveBusinessHours!"])
        guard case let .item(confirm)? = remove.submenu?.last else {
            return XCTFail("no confirmation")
        }
        XCTAssertEqual(confirm.action, .removeBusinessHours)
        let location = profileRowInteraction(.location(address: "Main St", hasMap: true), context: self.context)
        XCTAssertEqual(self.kinds(location.menu), ["openLocationInMaps", "copyLocation", "editBusinessLocation", "removeBusinessLocation!"])
    }

    /// Another user's rows keep their own menus (no Edit, no Remove).
    func test_otherUser_menusUnchanged() {
        let context = ProfileRowContext(accountIsFromUS: false, birthdayGiftAllowed: true, canTranslateBio: false)
        XCTAssertEqual(self.kinds(profileRowInteraction(.businessHours, context: context).menu), ["copyBusinessHours"])
        XCTAssertEqual(self.kinds(profileRowInteraction(.username(main: "a", additional: []), context: context).menu), ["copyUsername"])
    }

    /// The avatar's long press on your own photo: no Report Profile Photo (today's offers it, O §11 #8: not ported).
    func test_myProfile_avatarMenu_noReport() {
        XCTAssertEqual(profileAvatarMenu(hasPhoto: true, isPersonal: false, isVideo: false, isOwnPhoto: true), [])
        XCTAssertEqual(profileAvatarMenu(hasPhoto: true, isPersonal: false, isVideo: false).count, 1)
    }
}
