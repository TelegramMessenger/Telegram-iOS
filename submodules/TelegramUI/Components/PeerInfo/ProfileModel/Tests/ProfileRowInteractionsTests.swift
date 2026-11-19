import XCTest
@testable import ProfileModel

/// What a user's rows do on tap, long press and icon tap (report I §4), the action rows' actions (§5), and the
/// reaction mode and leading cards (§5, §7).
final class ProfileRowInteractionsTests: XCTestCase {
    private func item(_ kind: ProfileMenuItemKind, _ action: ProfileAction?) -> ProfileMenuEntry {
        return .item(ProfileMenuItem(kind: kind, action: action))
    }

    private func context(fromUS: Bool = false, giftsAllowed: Bool = true, canTranslateBio: Bool = true, canEdit: Bool = false) -> ProfileRowContext {
        return ProfileRowContext(accountIsFromUS: fromUS, birthdayGiftAllowed: giftsAllowed, canTranslateBio: canTranslateBio, canEdit: canEdit)
    }

    // MARK: Phone

    func test_phone_anonymous_tapsCollectible_noPhoneCall() {
        let interaction = profileRowInteraction(.phone("+888 0318 3796", isAnonymous: true), context: self.context())
        XCTAssertEqual(interaction.tap, .perform(.openPhoneCollectible))
        XCTAssertEqual(interaction.menu, [
            self.item(.telegramCall, .call(isVideo: false)),
            self.item(.telegramVideoCall, .call(isVideo: true)),
            self.item(.copyPhone, .copyPhone)
        ])
        XCTAssertNil(interaction.iconAction)
    }

    func test_phone_regular_tapOpensMenu_order() {
        let interaction = profileRowInteraction(.phone("+44 20 7946 0958", isAnonymous: false), context: self.context())
        XCTAssertEqual(interaction.tap, .menu)
        XCTAssertEqual(interaction.menu, [
            self.item(.telegramCall, .call(isVideo: false)),
            self.item(.telegramVideoCall, .call(isVideo: true)),
            self.item(.phoneCall, .phoneCall),
            self.item(.copyPhone, .copyPhone)
        ])
        XCTAssertNil(interaction.tip)
    }

    func test_phone_anonymousTip_notForUSAccounts() {
        XCTAssertEqual(profileRowInteraction(.phone("+888 0318 3796", isAnonymous: true), context: self.context(fromUS: false)).tip, .anonymousNumber)
        XCTAssertNil(profileRowInteraction(.phone("+888 0318 3796", isAnonymous: true), context: self.context(fromUS: true)).tip)
    }

    // MARK: Username

    func test_username_tapShares_iconShowsQr_menuCopies() {
        let interaction = profileRowInteraction(.username(main: "peter", additional: ["pete"]), context: self.context())
        XCTAssertEqual(interaction.tap, .perform(.shareUsername))
        XCTAssertEqual(interaction.iconAction, .showQrCode)
        XCTAssertEqual(interaction.menu, [self.item(.copyUsername, .copyUsername)])
    }

    // MARK: A group's link and description (slice 5a)

    /// Today's group link (`PeerInfoProfileItems.swift:687-723`): a tap shares it, the QR icon opens the QR screen, and a
    /// long press copies the link itself (`https://t.me/…`, "Link copied"), not "@name".
    func test_groupLink_tapShares_iconShowsQr_menuCopiesTheLink() {
        let interaction = profileRowInteraction(.groupLink(main: "group", additional: []), context: self.context())
        XCTAssertEqual(interaction.tap, .perform(.shareUsername))
        XCTAssertEqual(interaction.iconAction, .showQrCode)
        XCTAssertEqual(interaction.menu, [self.item(.copyGroupLink, .copyGroupLink)])
    }

    /// Today's description menu (`PeerInfoScreenOpenBio.swift`): the group's Copy title, then Translate when the text is
    /// translatable.
    func test_groupDescription_copyAndTranslate() {
        XCTAssertEqual(profileRowInteraction(.groupDescription("Bonjour"), context: self.context(canTranslateBio: true)).menu, [
            self.item(.copyDescription, .copyBio),
            self.item(.translateBio, .translateBio)
        ])
        let plain = profileRowInteraction(.groupDescription("Hello"), context: self.context(canTranslateBio: false))
        XCTAssertEqual(plain.menu, [self.item(.copyDescription, .copyBio)])
        XCTAssertEqual(plain.tap, ProfileRowTap.none)
    }

    /// A group's warning copies the description it replaces, as today's (`bioContextAction` on the warning, PIT:724-754,
    /// :886-905; M quirk 28); none over an empty description.
    func test_groupWarnings_copyTheDescription() {
        for row: ProfileInfoRow in [.fakeGroupWarning(canCopy: true), .scamGroupWarning(canCopy: true)] {
            let interaction = profileRowInteraction(row, context: self.context(canTranslateBio: false))
            XCTAssertEqual(interaction.tap, ProfileRowTap.none)
            XCTAssertEqual(interaction.menu, [self.item(.copyDescription, .copyBio)])
        }
        for row: ProfileInfoRow in [.fakeGroupWarning(canCopy: false), .scamGroupWarning(canCopy: false)] {
            XCTAssertEqual(profileRowInteraction(row, context: self.context()).menu, [])
        }
    }

    // MARK: Birthday

    func test_birthday_todayAllowed_tapGifts() {
        let interaction = profileRowInteraction(.birthday("Nov 10", isToday: true), context: self.context(giftsAllowed: true))
        XCTAssertEqual(interaction.tap, .perform(.sendGift))
        XCTAssertEqual(interaction.iconAction, .sendGift)
        XCTAssertEqual(interaction.menu, [self.item(.copyBirthday, .copyBirthday)])
    }

    func test_birthday_todayDisallowed_iconStillGifts_tapNone() {
        let interaction = profileRowInteraction(.birthday("Nov 10", isToday: true), context: self.context(giftsAllowed: false))
        XCTAssertEqual(interaction.tap, ProfileRowTap.none)
        XCTAssertEqual(interaction.iconAction, .sendGift)
    }

    func test_birthday_notToday_noTapNoIcon() {
        let interaction = profileRowInteraction(.birthday("Jun 10, 1990", isToday: false), context: self.context())
        XCTAssertEqual(interaction.tap, ProfileRowTap.none)
        XCTAssertNil(interaction.iconAction)
        XCTAssertEqual(interaction.menu, [self.item(.copyBirthday, .copyBirthday)])
    }

    // MARK: Bio and note

    func test_bio_translateOnlyWhenTranslatable() {
        XCTAssertEqual(profileRowInteraction(.bio("Bonjour"), context: self.context(canTranslateBio: true)).menu, [
            self.item(.copyBio, .copyBio),
            self.item(.translateBio, .translateBio)
        ])
        let plain = profileRowInteraction(.bio("Hello"), context: self.context(canTranslateBio: false))
        XCTAssertEqual(plain.menu, [self.item(.copyBio, .copyBio)])
        XCTAssertEqual(plain.tap, ProfileRowTap.none)
    }

    // Today's note menu (`PeerInfoScreenOpenNote.swift:13-74`): Copy and Edit, Edit only where the profile edits (slice 3a).
    func test_note_copyAndEdit_whereEditable() {
        let editable = profileRowInteraction(.note("met at the conference"), context: self.context(canEdit: true))
        XCTAssertEqual(editable.menu, [self.item(.copyNote, .copyNote), self.item(.editNote, .editNote)])
        XCTAssertEqual(editable.tap, ProfileRowTap.none)
        XCTAssertEqual(profileRowInteraction(.note("met at the conference"), context: self.context(canEdit: false)).menu, [self.item(.copyNote, .copyNote)])
    }

    func test_warnings_inert() {
        for row: ProfileInfoRow in [.fakeWarning, .scamWarning] {
            let interaction = profileRowInteraction(row, context: self.context())
            XCTAssertEqual(interaction.tap, ProfileRowTap.none)
            XCTAssertEqual(interaction.menu, [])
            XCTAssertNil(interaction.iconAction)
        }
    }

    // MARK: Action rows

    func test_actionRowActions() {
        XCTAssertEqual(profileActionRowAction(.addToContacts), .addContact)
        XCTAssertEqual(profileActionRowAction(.unblock), .unblock)
        XCTAssertEqual(profileActionRowAction(.block), .block)
        XCTAssertEqual(profileActionRowAction(.report), .report)
        XCTAssertEqual(profileActionRowAction(.encryptionKey), .encryptionKey)
        XCTAssertEqual(profileActionRowAction(.deleteReaction), .deleteReaction)
        XCTAssertEqual(profileActionRowAction(.banAndReportReaction), .reportReaction)
    }

    private func kinds(_ menu: [ProfileMenuEntry]) -> [ProfileMenuItemKind] {
        return menu.compactMap { entry in
            if case let .item(item) = entry {
                return item.kind
            }
            return nil
        }
    }

    func test_businessHours_tapExpands_menuCopies() {
        let interaction = profileRowInteraction(.businessHours, context: ProfileRowContext(accountIsFromUS: false, birthdayGiftAllowed: true, canTranslateBio: false))
        XCTAssertEqual(interaction.tap, .expand)
        XCTAssertEqual(self.kinds(interaction.menu), [.copyBusinessHours])
    }

    func test_location_withMap_tapOpens_menuOpensAndCopies() {
        let interaction = profileRowInteraction(.location(address: "Main St 1", hasMap: true), context: ProfileRowContext(accountIsFromUS: false, birthdayGiftAllowed: true, canTranslateBio: false))
        XCTAssertEqual(interaction.tap, .perform(.openLocation))
        XCTAssertEqual(self.kinds(interaction.menu), [.openLocationInMaps, .copyLocation])
    }

    func test_location_withoutMap_noTap_menuCopies() {
        let interaction = profileRowInteraction(.location(address: "Main St 1", hasMap: false), context: ProfileRowContext(accountIsFromUS: false, birthdayGiftAllowed: true, canTranslateBio: false))
        XCTAssertEqual(interaction.tap, .none)
        XCTAssertEqual(self.kinds(interaction.menu), [.copyLocation])
    }

    func test_location_emptyAddress_noCopy() {
        let interaction = profileRowInteraction(.location(address: "", hasMap: true), context: ProfileRowContext(accountIsFromUS: false, birthdayGiftAllowed: true, canTranslateBio: false))
        XCTAssertEqual(self.kinds(interaction.menu), [.openLocationInMaps])
    }

    func test_alsoMention_actsOnATapOnly() {
        // Today's username row opens an "also" mention's collectible on a tap; a long tap does nothing
        // (`if case .tap = type`, PeerInfoProfileItems).
        XCTAssertEqual(profileAdditionalUsernameAction(mention: "@alice", isLongTap: false), .openAdditionalUsername("alice"))
        XCTAssertEqual(profileAdditionalUsernameAction(mention: "bob", isLongTap: false), .openAdditionalUsername("bob"))
        XCTAssertNil(profileAdditionalUsernameAction(mention: "@alice", isLongTap: true))
    }
}
